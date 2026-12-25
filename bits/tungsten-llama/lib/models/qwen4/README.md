# Qwen4-35B-A3B NVFP4

Follow the [setup and CLI instructions](../../../README.md) to prepare
the checkpoint and launch the native runner. The importer honors
`OLLAMA_MODELS`. The prepared directory defaults to
`~/.cache/tungsten/qwen4-35b-a3b-nvfp4`. Set `QWEN4_DIR` to an absolute path
during preparation and inference to choose a different directory.

See the [packed expert benchmark](#packed-expert-benchmark) for the
December 24 comparison, per-request data and reproduction commands.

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
activations and weights. At eight tokens or more, the router groups
assignments by expert. A SIMD group decodes a packed weight once for
up to four tokens assigned to that expert. The gate/up and down projections
write to the original token and expert slots so the final sum stays in
routing order. The low ten bits of each routing entry hold the original
slot, enough for 128 rows of eight experts. The upper bits give the
number of inputs handled by the first entry in a group. Other entries
have length zero and skip the projection. Each attention query sees only
its causal prefix. GatedDeltaNet updates its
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
572.5 MiB of Metal buffer capacity per model with MTP off. The process retains prompt
IDs and activations in memory until eviction or exit. No cache files are
written. Use separate processes or disable reuse when requests require
isolation.

## Decode and speculative generation

The default `QWEN4_DECODE=fused` path uses the
[decode kernels](../../kernels/qwen4_decode.metal). A SIMD group reads
the input once for both gate and up projections and writes the gated
activation directly. The shared expert runs in the same launches as the
routed experts. A second kernel computes both down projections. The
last reduction keeps the router's slot order. The hyper-connection up
projection also reduces the four streams directly, and the GatedDeltaNet
query and key normalizations run alongside the controls. To compare with
the previous dispatch sequence, set `QWEN4_DECODE=split`.

The checkpoint includes a single BF16 multi-token prediction (MTP) layer.
The target always decides which tokens to emit. Choose the proposal
budget with `QWEN4_MTP`.

| Value | Behavior |
| --- | --- |
| `0` or unset | Fused greedy decoding without the extra draft weights. |
| `1`, `2` or `3` | Fixed maximum draft length. The final round respects the remaining output budget. |
| `auto` | Choose zero through three proposals using measured time and observed acceptance. |

With MTP, use batched prefill and bit-exact projections. The default
`tile` and the reference `rows` paths work. A fixed depth requires a
chunk size of at least depth plus one. Adaptive mode reduces its upper
limit to fit the configured chunk. Scalar decode, a chunk of one and
`mma` cannot verify drafts.

The adaptive controller estimates tokens per millisecond at each depth.
It multiplies conditional acceptance probabilities to estimate how
often the whole prefix through each proposal survives. A round commits
that accepted prefix and one target prediction. The time estimate is
the median of the last five rounds at that depth. This keeps initial
weight reads and kernel compilation from dominating the estimate.
The controller occasionally tries a different depth and retains timing
and acceptance estimates across requests. A zero-draft round still
advances the draft KV cache so prediction can resume at any token.

### GPU scheduling and state

The draft layer pairs the target's four residual streams with the next
token embedding. The BF16 projection keeps two rows in registers for
a verification pair and eight for its four residual streams per row.
Longer inputs use eight-row panels with a bounded tail. A single draft
token uses a BF16 expert gather with one output channel per SIMD group.
During prefill the draft only needs to produce keys and values.
A prompt of length *n* has *n* target KV rows and *n* − 1 draft
rows. On a prefix hit, the first new token completes the missing pair
at the boundary.

Drafts feed subsequent embedding lookups through an integer Metal buffer.
The runner submits the target embedding and first layer on the same queue
without waiting for the CPU to read the guesses. It gathers the known
token's n-gram rows while the GPU runs. The CPU packs 16 records of 76
bytes into one shared Metal buffer per token. It encodes layers two
through five before waiting for the tentative IDs. The gather fills
their records before this command buffer can be committed.

The fused decoder builds the 2,048 × 32 rotary phases once using
double-precision BLAS. On macOS the Tungsten bridge resolves Accelerate's
`cblas_dgemm`. The CPU writes the sine and cosine tables into shared Metal
buffers once. One kernel then normalizes heads, rotates the first 64
elements, separates gates and writes K/V directly into the cache.
The draft's rotary position leads its KV position by one. Interior
blocks also combine residual updates with the next normalization.

Attention reduces the maximum in eight SIMD groups, computes exponentials
in parallel and preserves the ordered denominator and weighted-value sums.
The two loops unroll by 16 and 8 respectively. The paired expert gate uses
one SIMD group per threadgroup. The shared expert down projection
unrolls by eight while the final weighted expert sum stays serial.

Both prompt and decode kernels unpack an NVFP4 byte into two half
values using unsigned shifts encoded as constant multiplications and
bit masks. The low nibble supplies the first value, including its sign.
The scalar and grouped paths explicitly round the high-nibble multiply-add
before applying the block scale. During verification, shared and distinct
expert assignments use separate loops so a single input needs only one
set of accumulators.

The two-row target shares the weights of both hyper-connection
projections, the paired BF16 projections, the shared expert, and any
routed experts selected by both rows. Each SIMD group computes one
BF16 query channel for both rows. The paired BF16 control, router and
key/value projections unroll all 64 steps of the per-lane dot product.
The router keeps eight candidates per lane and removes each winner
without dynamically indexing the candidate array.
[The Metal kernels](../../kernels/qwen4_decode.metal)
also combine query normalization, key normalization and recurrent gate
calculations. Three- and four-row verification use smaller matrix tiles
than bulk prefill. Every row preserves the greedy reduction order.

During two-row verification the down projection combines the eight
routed experts and the gated shared expert in threadgroup memory.
`QWEN4_PAIR_SUM=0` restores the separate reduction. In fused fixed-depth
one mode, the runner enqueues the next draft on the same Metal queue
before the host reads the target result. Both draft inputs populate KV.
The GPU selects one residual, input, injection vector and visible length
before projecting the live query and computing attention. Two token
buffers keep the previous verdict readable. A miss leaves an unused
draft KV row that the next round replaces. Set `QWEN4_AHEAD=0` for the
host-scheduled control.

The optional `QWEN4_DRAFT_HEAD=short` scores 40,000 candidate IDs per
proposal. It keeps the first 32,768 IDs, the last 512 IDs and the
highest-scoring ID in each intervening block of 32 from the previous
target's first row. That row remains valid even on a miss. The target
still evaluates all 248,320 IDs for each verification row. The short
head can lower acceptance for rare tokens. The default is `full`.
Each row uses 2,048 packed bytes and 64 scale bytes. The short head
requests 84,480,000 weight and scale bytes per proposal. The full
head requests 524,451,840. These are logical reads. Actual external
memory traffic depends on caching and load granularity.

For a single proposal the target saves the key, per-channel delta and
decay for the first recurrent update in each of 30 layers. That costs
741,120 bytes per pair in place of a 60 MiB intermediate state write.
If the proposal fails, the same queue replays the first update against
the original slot. Wider blocks retain explicit intermediate states.
Set `QWEN4_REPLAY=0` to keep eager checkpoints at every width.

On disagreement, the runner selects the recurrent and convolution
states for the accepted prefix and restores n-gram history. Tentative
attention rows remain outside the next causal prefix. The following
round rebuilds draft keys and values for accepted tokens from the real
target residuals, replacing the draft layer's own predictions.

MTP maps about 1.60 GiB of additional weights. It increases the maximum
capacity of the four prompt snapshots from 572.5 to 604.5 MiB.
Beyond depth one, each additional supported draft position reserves
about 63 MiB of working space for recurrent and convolution states, plus
logit scratch. The default chunk size allows `auto` to use depth three.

## Metal tuning and verification

The default runner uses the M3 Max schedules in `Qwen4.plans`. The
[projection kernels](../../kernels/qwen4_mv.metal) specialize the input
width and rows per SIMD group. Paired QKV and Z have separate grids
(`2x64` and `2x32`) from the corresponding single-row grids.
The [fused kernels](../../kernels/qwen4_fused.metal)
combine the bottleneck and injection projections, pair BF16 matrices
that share an input, and reduce synchronization in attention and routing.
The Metal queue receives layer one, then layers two through five,
then groups of five as the host encodes the next group. Set `QWEN4_SCALAR=1` to use the original
single-row projection kernels, separate operations and single submission.

Run from the Tungsten checkout after preparing the weights. Only the
kernel test can run without a checkpoint.

```sh
export BIT_HOME="$PWD/bits"
build_dir=$(mktemp -d)
bin/tungsten -o "$build_dir/check" --release "$PWD/bits/tungsten-llama/tests/qwen4_kernels.w"
bin/tungsten -o "$build_dir/state" --release "$PWD/bits/tungsten-llama/tests/qwen4_prefill.w"
bin/tungsten -o "$build_dir/tune" --release "$PWD/scripts/bench/autotune_qwen4.w"
bin/tungsten -o "$build_dir/verify-tune" --release "$PWD/scripts/bench/autotune_qwen4_verify.w"
bin/tungsten -o "$build_dir/bench" --release "$PWD/scripts/bench/qwen4_bench.w"
scripts/bench/perf_lock.sh "$build_dir/check"
scripts/bench/perf_lock.sh "$build_dir/state"
scripts/bench/perf_lock.sh env QWEN4_MTP=1 "$build_dir/state"
scripts/bench/perf_lock.sh env QWEN4_MTP=auto "$build_dir/state"
scripts/bench/perf_lock.sh ruby bits/tungsten-llama/tests/qwen4_smoke.rb
scripts/bench/perf_lock.sh "$build_dir/tune" > "$build_dir/tuning.jsonl"
scripts/bench/perf_lock.sh env QWEN4_MTP=1 QWEN4_DRAFT_HEAD=short "$build_dir/verify-tune" > "$build_dir/verifier.jsonl"
scripts/bench/perf_lock.sh ruby scripts/bench/qwen4_compare.rb "$build_dir/bench" --prefill
scripts/bench/perf_lock.sh ruby scripts/bench/qwen4_compare.rb "$build_dir/bench" --ollama
scripts/bench/perf_lock.sh ruby scripts/bench/qwen4_compare.rb "$build_dir/bench" --prefix --ollama
scripts/bench/perf_lock.sh ruby scripts/bench/qwen4_compare.rb "$build_dir/bench" --latency --ollama
scripts/bench/perf_lock.sh ruby scripts/bench/qwen4_compare.rb "$build_dir/bench" --decode --ollama
```

The tuner compares 17 matrix shapes on real weights. It sweeps one, two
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

The [verifier tuner](../../../../../scripts/bench/autotune_qwen4_verify.w)
measures two-token verification and the short draft head separately.
Use the default fused, tiled path with paired expert reduction. It uses
the prepared weights, deterministic activations and synthetic expert
selections with 0, 2, 3, 4 or 8 shared experts. Attention covers pairs
whose second row has 128, 512 or 2,048 visible tokens.

Each JSON line contains the current schedule in `control`, rejected
alternatives in `rejected`, and seven GPU timings per valid schedule in
`us` (microseconds per dispatch). Compare medians across runs. A plain
number is the threadgroup size. Fixed-size kernels have only a control.
The tuner checks every output word against the current kernel on one
binding before rotating through the available layers for timing. The
recurrent probe checks the compact update by default. With
`QWEN4_REPLAY=0` it checks the full intermediate state. It clears
first-row decay to make the in-place update repeatable. The `calls` count estimates the cost of one scenario. Choose
one overlap and one context length when estimating a verification round.
These isolated timings omit other work and can benefit from warm caches.
Validate promising changes with the state and generation tests before
changing a default.

The [state test](../../../tests/qwen4_prefill.w) checks all recurrent
and convolution state, all populated K/V rows and all 248,320 logits at
2, 3, 65, 79 and 137 tokens against individual steps. Run it at the default
chunk size with the default `tile` kernel. It also checks a changed suffix,
truncation to an intermediate checkpoint, a full hit, continuation after
a hit, and eviction. With MTP it forces every possible accepted prefix up to the
configured depth, then checks every live target state buffer, all scores
and continuation. Synthetic timing tests cover learning, cold starts,
budget caps and a switch back to ordinary decoding.
The kernel test requires exact tile results and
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

With `--decode`, the configurations share the same prompt cache
and tiled prefill. They compare split decode, fused decode, each
supported fixed depth and the adaptive controller on nine requests.
The benchmark checks every native output ID, validates the draft
counters and prints how often each depth ran. It also prints the
SHA-256 of all native output IDs in request order (little-endian
uint32). Use `--reverse` to run adaptive decoding first. Ollama runs
last in both orders.

### Measuring verification separately

[The phase driver](../../../../../scripts/bench/qwen4_phases.w) fences
each draft before timing the two-row target. It includes the host and
device work of verification. Use the ordinary driver for overlapped
throughput. [The powered comparison](../../../../../scripts/bench/qwen4_power.rb)
runs the same prompts on both builds and a temporary loopback Ollama
server, checks all native IDs and records CPU, GPU and power samples.
It requires a Mac laptop on external power, at least 85% idle CPU and
at most 10% GPU usage before each configuration. Exit 75 indicates a
power or activity interruption. Only use results marked complete.

Run it under `scripts/bench/perf_lock.sh` with the pack directory and
a fresh output directory as arguments. Add `--reverse` to run Ollama
first. With `--short-only`, it compares the previous short head, the
current short head with eager checkpoints, the current short head with
replay, and Ollama. This comparison skips both phase drivers.
A full pack contains old and new release builds of the ordinary
driver (`previous`, `current`) and phase driver (`phase_previous`, `phase`),
their SHA-256 `checksums` manifest, and the validated `previous-ids.u32le`
from the December 21 comparison. Each binary must resolve its own kernel
sources. Rebuilding an old driver against current kernels invalidates the
control.

### Packed expert benchmark

On December 24, 2026 an M3 Max with 64 GiB ran
[`4b7e6dc5e`](https://github.com/tungsten-lang/tungsten/commit/4b7e6dc5ef12d8774945b6b4748682827d701999)
(baseline), [`a2f667d5b`](https://github.com/tungsten-lang/tungsten/commit/a2f667d5b7f13c35e4ab44b65fb4f6456f1b4174)
(packed FP4 and paired BF16 changes) and Ollama 0.40.25 (MLX 0.33.0).
All three used `qwen4:35b-a3b-nvfp4`, the same raw chat template with
reasoning off, greedy selection and a 2,048-token context. Both Tungsten
builds used `QWEN4_MTP=1 QWEN4_DRAFT_HEAD=short`, fused decode, 64-token
tiled prefill, prefix reuse, paired reduction, draft overlap and compact
replay. The target still scored the full vocabulary.

Rows are in execution order. Each column is a separate median over seven
128-token replies. Total time is computed per request before taking the
median. The [workload](../../../../../scripts/bench/qwen4_compare.rb)
includes three fresh questions, three follow-ups about a shared passage
and one exact repeat. Timings exclude the 64-token warm-up and 128-token
passage prime.

| Order | Engine | Decode tokens/s | First token (ms) | Total (s) |
| --- | --- | ---: | ---: | ---: |
| Tungsten first | Baseline | 77.16 | 146.0 | 1.792 |
| | Packed | 109.20 | 102.0 | 1.262 |
| | Ollama | 100.66 | 110.1 | 1.372 |
| Ollama first | Ollama | 104.12 | 105.6 | 1.374 |
| | Packed | 109.29 | 98.0 | 1.254 |
| | Baseline | 99.92 | 111.0 | 1.367 |

**Against Ollama**, the packed build decoded 8.48% and 4.97% faster.
Its median total latency fell by 8.00% and 8.72%. It finished sooner in
14 of 14 timed pairs and decoded faster in 13. Ollama returned the first
token sooner in eight pairs, including all six fresh questions. A full
prefix hit took 5 ms to the first token in both Tungsten builds.
Tungsten measures generation internally. Ollama timings include loopback
HTTP and streaming buffers. The table uses 127 intervals from the first
to last token or text fragment. Ollama's own eval rates were 99.33 and
103.36 tokens/s.

**Against the baseline**, throughput rose by 41.53% and 9.38%. The
baseline was much slower when it ran first. The packed build ran second
both times, so the two passes cannot separate kernel gains from order
or changing load. In a separate test under contention, alternating the
decode kernels in four-round blocks inside one loaded model gave 4.82%
and 10.04% higher pooled throughput across 436 matched rounds per pass.
That test held prefill fixed and measured only Tungsten.

All four native runs matched the same 1,088 output IDs across all nine
requests. Each accepted 398 of 488 timed proposals. Ollama matched the
input and output lengths on all nine requests in both orders. Its text
stream does not establish token identity. The
[kernel test](../../../tests/qwen4_kernels.w) checks both unpackers
on all 256 bytes, including signed zero. The matrix tuner tested 187
alternatives on 17 shapes. All 24 NVFP4 alternatives passed. It rejected
39 MXFP8 alternatives for bit differences and installed no schedules.

#### Reproduce the comparison

From the repository root, recompute the table from the
[saved measurements](../../../docs/qwen4-packed-2026-12-24.json) with
Ruby alone. The file stores one shared reference sequence, split by
request, and the original timing and counter fields for all six runs.
The [report script](../../../../../scripts/bench/qwen4_packed.rb)
checks the prompt digest and the little-endian uint32 reference digest.

```sh
ruby scripts/bench/qwen4_packed.rb
```

For a new run, prepare the weights as in the [package README](../../../README.md).
Use a checkout containing both commits and a release-capable compiler.
The preparation command extracts each revision into its own directory,
checks the model path in each binary and records the source and executable
hashes. Keep the directory in place while running both orders.

```sh
mkdir -p build/bench
work=$(mktemp -d "$PWD/build/bench/qwen4.XXXXXXXX")
ruby scripts/bench/qwen4_packed.rb --prepare "$work/pack"
scripts/bench/perf_lock.sh caffeinate -i ruby scripts/bench/qwen4_power.rb "$work/pack" "$work/normal" --packed
scripts/bench/perf_lock.sh caffeinate -i ruby scripts/bench/qwen4_power.rb "$work/pack" "$work/reverse" --packed --reverse
ruby scripts/bench/qwen4_packed.rb "$work/normal" "$work/reverse"
```

The runner checks AC power, waits for ten consecutive quiet samples
before the first engine and three before each later engine, and monitors
power and competing CPU activity during generation. On exit 75, rerun
only the interrupted order with a fresh output path and pass that path
to the report command. The report checks completion, order, prompts,
all native IDs and Ollama lengths before comparing runs.

### Adaptive decoding on M3 Max, 64 GiB, 2026-12-21

Tungsten and Ollama 0.40.25 used the same Qwen 4 35B A3B NVFP4 weights,
raw chat template, greedy decoding and 2,048-token window. The previous
build used the sources immediately before these changes and the same
release compiler. The Mac started A at 89.48% CPU idle and 0% GPU use, and B at 88.3% CPU idle and 3% GPU use.

Run A began after 45 quiet seconds and ran the native modes back to
back, followed by Ollama. Throughput fell late in this run. Run B
started with Ollama, then ran the native modes in reverse order. It
required two more quiet samples before each native configuration.
Quiet samples required at least 85% CPU idle and at most 10% GPU use.
Both runs held the performance lock.

Run B had multi-minute gaps in the activity log during its last three
configurations. Those timings are excluded from the table and retained
in the raw results. The laptop reported a discharging battery. The wide
variation between runs prevents a reliable speed ranking across engines.
In run A, fixed depth one improved the previous single-draft median
from 53.84 to 71.07 tokens/s (+32%). In the uninterrupted part of run B,
adaptive decoding reached 67.63 tokens/s and Ollama reached 103.32.

The three workload columns give **first token in ms · decode tokens/s ·
total seconds**. Each is a median over three questions or a single
exact repeat. The last column is the median decode rate across all seven
timed requests. Each reply had 128 tokens. The 64-token warm-up and
128-token shared-passage prime were excluded from timings.

| Run | Mode | Fresh questions | Shared passage | Exact repeat | Median tok/s |
| --- | --- | ---: | ---: | ---: | ---: |
| A | Previous fused | 155.0 · 56.52 · 2.404 | 131.0 · 55.03 · 2.439 | 5.0 · 54.91 · 2.318 | 55.03 |
| A | Previous MTP 1 | 165.0 · 56.29 · 2.415 | 145.0 · 53.20 · 2.530 | 6.0 · 54.16 · 2.351 | 53.84 |
| A | Fused | 159.0 · 59.29 · 2.310 | 149.0 · 55.80 · 2.434 | 5.0 · 53.65 · 2.372 | 56.29 |
| A | MTP 1 | 263.0 · 73.24 · 2.001 | 177.0 · 71.07 · 1.963 | 5.0 · 66.95 · 1.902 | 71.07 |
| A | MTP 2 | 163.0 · 45.91 · 2.923 | 147.0 · 45.54 · 2.936 | 6.0 · 40.84 · 3.116 | 45.54 |
| A | MTP 3 | 242.0 · 35.63 · 3.806 | 214.0 · 36.57 · 3.695 | 6.0 · 35.09 · 3.625 | 35.63 |
| A | Adaptive | 291.0 · 49.11 · 2.878 | 256.0 · 46.85 · 3.063 | 9.0 · 37.88 · 3.362 | 47.28 |
| A | Ollama stream | 240.9 · 53.82 · 2.553 | 349.5 · 57.53 · 2.541 | 69.2 · 50.48 · 2.585 | 55.43 |
| B | MTP 1 | 336.0 · 46.03 · 3.083 | 271.0 · 47.53 · 2.945 | 8.0 · 47.53 · 2.680 | 47.53 |
| B | MTP 2 | 182.0 · 44.73 · 2.998 | 141.0 · 44.88 · 2.978 | 8.0 · 41.96 · 3.035 | 44.73 |
| B | MTP 3 | 163.0 · 41.02 · 3.255 | 137.0 · 41.71 · 3.190 | 5.0 · 42.70 · 2.979 | 41.71 |
| B | Adaptive | 280.0 · 63.79 · 2.268 | 171.0 · 67.63 · 2.084 | 5.0 · 80.03 · 1.592 | 67.63 |
| B | Ollama stream | 109.4 · 98.78 · 1.395 | 189.5 · 103.68 · 1.397 | 44.2 · 103.32 · 1.273 | 103.32 |

Depth counts include the final plain step when just one token remains.
The acceptance fraction counts drafts across the seven timed requests.

| Run | Mode | Depth 0 | Depth 1 | Depth 2 | Depth 3 | Accepted |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| A | MTP 1 | 3 | 486 | 0 | 0 | 400/486 |
| A | MTP 2 | 3 | 6 | 385 | 0 | 495/776 |
| A | MTP 3 | 3 | 5 | 1 | 353 | 527/1066 |
| A | Adaptive | 12 | 468 | 5 | 4 | 400/490 |
| B | MTP 1 | 3 | 486 | 0 | 0 | 400/486 |
| B | MTP 2 | 3 | 6 | 385 | 0 | 495/776 |
| B | MTP 3 | 3 | 5 | 1 | 353 | 527/1066 |
| B | Adaptive | 6 | 471 | 5 | 4 | 403/493 |

Every native mode matched all 1,088 saved output IDs, including the
warm-up and prime. The SHA-256 digest of their little-endian uint32
encoding was `2e442edc62b35623e1e170315116664025a9f04d7192175e1e9365e57999b4c0`.
Ollama reported the same prompt lengths. The streaming comparison
includes local HTTP overhead and checks output length only. Tungsten
times generation internally. Decode timing uses 127 intervals from the
first token to the last token or streamed text fragment.

### Decode benchmark on M3 Max, 64 GiB, 2026-12-15

Tungsten and Ollama used `qwen4:35b-a3b-nvfp4`, the same chat
template, greedy decoding and a 2,048-token context.

The paired test rotated all three modes on one loaded model. Each mode
restored the same prompt snapshot, then generated 63 additional tokens
after the first. There were three passes per question, with a different
mode going first each time. All generated IDs matched. Values below
are median decode tokens per second. Draft counts are per pass.

| Question | Split | Fused | Fused with MTP | Drafts accepted |
| --- | ---: | ---: | ---: | ---: |
| Primes | 52.59 | 54.45 | 51.39 | 27/36 |
| Binomial theorem | 52.46 | 54.26 | 59.21 | 31/31 |
| Ruby heap | 52.37 | 54.17 | 54.08 | 29/34 |
| All nine trials | 52.46 | 54.36 | 54.08 | |

Fused decode beat split decode in 9 of 9 pairs, with a 3.6% higher
median rate. Speculation helped most when the draft head correctly
predicted every proposal. Its overall median was close to that of the
fused decoder, so it remains opt-in.

Two separate full runs used `--decode --ollama` with 128-token replies.
Run B reversed the order of the native configurations. Each cell gives
**first token in milliseconds · decode tokens/s · total seconds**.
Different questions and shared passages each have three timed requests.
Each run includes a single exact repeat.

| Run | Configuration | Different questions | Shared passage | Exact repeat |
| --- | --- | ---: | ---: | ---: |
| A | Split | 294 · 42.42 · 3.288 | 175 · 42.75 · 3.146 | 5 · 52.48 · 2.425 |
| A | Fused | 157 · 54.62 · 2.484 | 135 · 53.05 · 2.528 | 5 · 53.23 · 2.391 |
| A | Fused + MTP | 163 · 52.72 · 2.570 | 140 · 53.07 · 2.538 | 5 · 53.32 · 2.387 |
| A | Ollama stream | 122.7 · 81.13 · 1.688 | 204.6 · 82.24 · 1.719 | 58.2 · 77.09 · 1.706 |
| B | Split | 154 · 52.76 · 2.561 | 132 · 50.84 · 2.629 | 5 · 50.76 · 2.507 |
| B | Fused | 155 · 54.11 · 2.502 | 131 · 52.83 · 2.544 | 5 · 52.87 · 2.407 |
| B | Fused + MTP | 161 · 54.62 · 2.484 | 138 · 53.61 · 2.514 | 5 · 52.50 · 2.424 |
| B | Ollama stream | 133.8 · 78.27 · 1.756 | 222.4 · 82.52 · 1.739 | 62.2 · 75.76 · 1.739 |

The Mac started A at 90% CPU idle and 10% GPU utilization, B at
98% and 0%, and the paired test at 95% and 4%. The performance lock
serialized all measurements. Compare the paired test to estimate the
effect of fusion since decode throughput varied with run order.

Both full runs accepted 486 of 588 proposals (82.7%). All three native
modes matched the previous executable's 1,088 token IDs, including the
warm-up and passage prime. The SHA-256 digest was
`2e442edc62b35623e1e170315116664025a9f04d7192175e1e9365e57999b4c0`.
Ollama reported the same input lengths. The streaming API reports text,
so the token comparison covers the native modes only.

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
